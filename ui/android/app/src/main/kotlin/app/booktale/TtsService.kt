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
import java.util.TreeMap
import java.util.concurrent.Executors

/**
 * Read-aloud playback that survives the UI closing.
 * Pulls segments from Rust, synthesizes each to a file with Android TextToSpeech,
 * and plays the files through one Media3 player (lock screen + headset controls for free).
 *
 * Utterance and media ids are "<generation>-<segment index>": every restart bumps the
 * generation, so late callbacks from a previous run are ignored instead of corrupting this one.
 */
// Online voices ("gemini:…" WAV, "eleven:…" Opus) come from Rust as cached files; a sentence the service
// can't deliver is spoken by the device voice instead, and the cloud rests for CLOUD_COOLDOWN_MS (spec §9.3).
// Downloaded voices (LocalVoice.kt) run on the phone on the same ordered worker; a failed sentence also
// falls back to the device voice. Android's own network voices ("…-network") go through TextToSpeech; when one
// fails (offline), that sentence is redone in its on-device twin and the network voice rests for the cooldown too.
class TtsService : MediaSessionService() {
    private lateinit var player: ExoPlayer
    private lateinit var session: MediaSession
    private lateinit var tts: TextToSpeech
    private val main = Handler(Looper.getMainLooper())
    private val dir by lazy { File(cacheDir, "tts") }
    private val texts = HashMap<String, String>()
    private val chapters = HashMap<String, Long>() // media id -> chapter id
    private val segments = HashMap<String, Int>() // place in Rust's queue: ids count from 0 after every restart
    private val files = HashMap<String, File>() // media id -> cloud audio (cache file); device audio is dir/<id>.wav
    private val ready = TreeMap<Int, String?>() // synthesized out of order, waiting for earlier ones (null = skip)
    private var nextAdd = 0 // index of the next segment the player gets
    private val cloud = Executors.newSingleThreadExecutor() // one request at a time, in order
    // Gemini takes ~5 s per sentence (about as long as the sentence plays), so it fetches the AHEAD queue at once;
    // flush() puts them back in order. ElevenLabs stays one at a time: its free plan refuses parallel requests.
    private val gemini = Executors.newFixedThreadPool(AHEAD)
    private var cloudKey: String? = null // for voiceName's service; null = none saved
    @Volatile private var cloudDownUntil = 0L // elapsedRealtime; device voice until then
    private var netDownUntil = 0L // network device voice failed: its on-device twin until then
    private var netFallback = false // the voice set now is a stand-in for a resting network voice
    private val langs = HashMap<String, String>() // media id -> segment language, to redo a sentence
    private val redone = HashSet<String>()
    private var voiceName = "" // chosen device voice ("" = default for the language)
    private var bookTitle = "Booktale"
    private var bookId = 0L
    private var heardFrom = 0L // elapsedRealtime since when sound plays uncounted; 0 = silent
    private val countHeard: Runnable = Runnable { count(); main.postDelayed(countHeard, COUNT_MS) }
    private var cover: Uri? = null
    private var sleepAtChapterEnd = false
    private var sleepAt = 0L // elapsedRealtime when the sleep timer pauses; 0 = off
    private val sleep = Runnable { player.pause(); sleepAt = 0 }
    private var countdownUntil = 0L // next chapter starts then (Figma 3.41b); 0 = none
    private val countdown = Runnable { countdownUntil = 0; player.play() }
    private var defaultLocale = Locale.US // the book's language (Novel Settings › Language, else its source's)
    private var voiceLang = "" // language of the voice currently set ("" = default)
    private var ttsReady = false
    @Volatile private var generation = 0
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
                segments[item.mediaId]?.let { RustTts.setPlaying(it, offsetMinutes()) }
                dropPlayed()
                fill()
            }

            // Statistics: the time sound really plays, whatever screen is on, if any.
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                main.removeCallbacks(countHeard)
                if (isPlaying) {
                    heardFrom = SystemClock.elapsedRealtime()
                    main.postDelayed(countHeard, COUNT_MS)
                } else {
                    count()
                    heardFrom = 0
                }
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (player.mediaItemCount > 0 && !resetting) paused = !playWhenReady
            }

            override fun onPlaybackStateChanged(state: Int) {
                if (state != Player.STATE_ENDED || resetting) return
                if (finished && inFlight == 0) {
                    RustTts.finished(offsetMinutes())
                    stopSelf()
                } else {
                    underruns++
                    android.util.Log.i("TtsService", "ran dry ($underruns)")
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
                    if (tts.voice?.isNetworkConnectionRequired == true && redone.add(id)) {
                        // Network voice unreachable: this sentence again in the on-device voice.
                        errors += "network voice: code $errorCode, on-device voice instead"
                        netDownUntil = SystemClock.elapsedRealtime() + CLOUD_COOLDOWN_MS
                        voiceLang = "\u0000" // make useVoice pick again
                        useVoice(langs[id].orEmpty())
                        deviceSynth(id, texts[id].orEmpty())
                        return@post
                    }
                    errors += "synth $id (${texts[id]?.length} chars): code $errorCode"
                    inFlight--
                    ready[indexOf(id)] = null
                    flush()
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
            intent.getFloatExtra("pitch", 0f).takeIf { it > 0 }?.let(::setPitch)
            setVoiceName(intent.getStringExtra("voice").orEmpty())
            defaultLocale = intent.getStringExtra("lang")?.takeIf { it.isNotEmpty() }?.let { Locale.forLanguageTag(it) } ?: Locale.US
            count() // the book before, up to here
            bookId = intent.getLongExtra("id", 0)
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
        count()
        heardFrom = 0
        main.removeCallbacks(countHeard)
        main.removeCallbacks(sleep)
        main.removeCallbacks(retry)
        main.removeCallbacks(countdown)
        session.release()
        player.release()
        tts.shutdown()
        cloud.shutdownNow()
        gemini.shutdownNow()
        Thread { LocalVoice.release() }.start() // waits for a sentence in progress
        super.onDestroy()
    }

    private fun offsetMinutes() = java.util.TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60_000

    /** Send the seconds heard since the last count; what is left of a second waits for the next. */
    private fun count() {
        if (heardFrom == 0L) return
        val s = (SystemClock.elapsedRealtime() - heardFrom) / 1000
        heardFrom += s * 1000
        if (s > 0 && bookId > 0) RustTts.listened(bookId, s.toInt(), offsetMinutes())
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

    /** The player shifts the pitch, so device, downloaded and online voices all follow, from the sentence playing. */
    private fun setPitch(pitch: Float) {
        player.playbackParameters = androidx.media3.common.PlaybackParameters(player.playbackParameters.speed, pitch)
    }

    fun control(method: String, arg: Any?) {
        when (method) {
            "speed" -> {
                player.setPlaybackSpeed((arg as Number).toFloat())
                fill() // faster playback needs more segments ready
            }
            "pitch" -> setPitch((arg as Number).toFloat())
            "next" -> player.seekToNextMediaItem()
            "previous" -> player.seekToPreviousMediaItem()
            "restart" -> { // Rust moved the queue (±15 s, another chapter): play from there
                startPaused = paused // not playWhenReady: that is also off while the first sentences are priming
                reset()
            }
            "pause" -> { cancelCountdown(); paused = true; startPaused = player.mediaItemCount == 0; player.pause() }
            "play" -> { cancelCountdown(); paused = false; startPaused = false; player.play() }
            "voice" -> { // applies from the next synthesized sentence
                setVoiceName(arg as String)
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
        "pitch" to player.playbackParameters.pitch.toDouble(),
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

    private fun setVoiceName(name: String) {
        voiceName = name
        cloudDownUntil = 0
        cloudKey = null
        if (RustTts.isCloud(name)) cloudKey = RustTts.cloudKey(name) // a pref read + Keystore decrypt: a few ms
    }

    private fun audioOf(id: String) = files[id] ?: File(dir, "$id.wav")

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
        segments.clear()
        files.clear()
        langs.clear()
        redone.clear()
        ready.clear()
        nextAdd = 0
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
            File(dir, "${old.mediaId}.wav").delete() // cloud files stay in the cache
            files.remove(old.mediaId)
            texts.remove(old.mediaId)
            segments.remove(old.mediaId)
            langs.remove(old.mediaId)
        }
    }

    /** Keep [AHEAD] (or [LOCAL_AHEAD]) x speed segments synthesized or in synthesis beyond the one playing. */
    private fun fill() {
        if (!ttsReady || resetting) return
        // A downloaded voice costs nothing to run ahead, and on slow phones the spare sentences cover a long one.
        val ahead = ((if (LocalVoice.isLocal(voiceName)) LOCAL_AHEAD else AHEAD) * maxOf(1f, player.playbackParameters.speed)).toInt()
        while (!finished && inFlight + ready.size + player.mediaItemCount - player.currentMediaItemIndex - 1 < ahead) {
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
            val (index, chapter, rest) = next.split('|', limit = 3)
            val lang = rest.substringBefore(':')
            val text = rest.substringAfter(':')
            if (netFallback && SystemClock.elapsedRealtime() >= netDownUntil) voiceLang = "\u0000" // try network again
            useVoice(lang)
            val id = "$generation-${produced++}"
            texts[id] = text
            langs[id] = lang
            chapters[id] = chapter.toLong()
            segments[id] = index.toInt()
            maxChars = maxOf(maxChars, text.length)
            inFlight++
            val key = cloudKey
            val local = LocalVoice.isLocal(voiceName)
            if (local || RustTts.isCloud(voiceName) && key != null && SystemClock.elapsedRealtime() >= cloudDownUntil) {
                val (voice, gen) = voiceName to generation
                val out = File(dir, "$id.wav")
                val speed = player.playbackParameters.speed // read here: the player belongs to the main thread
                synthStart[id] = SystemClock.elapsedRealtime()
                (if (voice.startsWith("gemini:")) gemini else cloud).execute {
                    if (gen != generation) return@execute // restarted meanwhile: don't spend the request
                    val r = if (local) {
                        LocalVoice.synth(voice, text, lang, speed, out).ifEmpty { out.path }
                    } else {
                        // An earlier sentence just failed: don't knock again until the cooldown ends.
                        val c = if (SystemClock.elapsedRealtime() < cloudDownUntil) "" else RustTts.synth(voice, key!!, text)
                        // Set here, not on main: the next queued request runs right after this one.
                        if (c.startsWith("!")) cloudDownUntil = SystemClock.elapsedRealtime() + CLOUD_COOLDOWN_MS
                        c
                    }
                    main.post {
                        if (!isCurrent(id)) return@post
                        if (r.isEmpty()) {
                            deviceSynth(id, text)
                        } else if (r.startsWith("!")) { // this sentence in the device voice (cloud rests a minute)
                            errors += "${if (local) "downloaded voice" else "cloud"}: ${r.drop(1)}"
                            android.util.Log.w("TtsService", errors.last())
                            deviceSynth(id, text)
                        } else {
                            files[id] = File(r)
                            onSynthesized(id)
                        }
                    }
                }
            } else {
                deviceSynth(id, text)
            }
        }
    }

    private fun deviceSynth(id: String, text: String) {
        tts.synthesizeToFile(text, null, File(dir, "$id.wav"), id)
    }

    /** Hand finished segments to the player in reading order (cloud and device finish out of order). */
    private fun flush() {
        while (true) {
            val e = ready.firstEntry() ?: return
            if (e.key != nextAdd) return
            ready.pollFirstEntry()
            nextAdd++
            e.value?.let { addToPlayer(it) }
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
        val all = tts.voices.orEmpty()
        var chosen = all.firstOrNull { it.name == voiceName }
        netFallback = false
        if (chosen != null && chosen.isNetworkConnectionRequired && SystemClock.elapsedRealtime() < netDownUntil) {
            // Resting network voice: its on-device twin ("…-network" -> "…-local"), else the language default.
            netFallback = true
            chosen = all.firstOrNull { it.name == voiceName.replace("-network", "-local") && !it.isNetworkConnectionRequired }
        }
        val want = if (lang.isEmpty()) defaultLocale else Locale.forLanguageTag(lang)
        if (chosen != null && chosen.locale.language == want.language) {
            tts.voice = chosen
            return
        }
        val result = tts.setLanguage(want)
        if (result < TextToSpeech.LANG_AVAILABLE) {
            errors += "no voice for '$lang' ($result), using default"
            tts.language = defaultLocale
        }
    }

    private fun onSynthesized(id: String) {
        inFlight--
        synthStart.remove(id)?.let { synthMs += SystemClock.elapsedRealtime() - it }
        // Some engines report success but write only a WAV header (e.g. voice data not downloaded).
        if (audioOf(id).length() <= WAV_HEADER_BYTES) {
            errors += "empty audio for $id (voice '$voiceLang' missing data?)"
            ready[indexOf(id)] = null
        } else {
            ready[indexOf(id)] = id
        }
        flush()
        fill()
    }

    private fun addToPlayer(id: String) {
        val item = MediaItem.Builder()
            .setMediaId(id)
            .setUri(Uri.fromFile(audioOf(id)))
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
    }

    companion object {
        const val ACTION_START = "app.booktale.tts.START"
        private const val AHEAD = 3
        private const val LOCAL_AHEAD = 8
        private const val COUNTDOWN_MS = 3000L
        private const val COUNT_MS = 30_000L
        private const val WAV_HEADER_BYTES = 44L
        private const val PRIME_CHARS = 150
        private const val CLOUD_COOLDOWN_MS = 60_000L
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
