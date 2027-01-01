package app.booktale

import java.io.File

import android.content.Intent
import android.graphics.Color
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** A fragment activity: androidx.biometric's unlock sheet (Hidden Shelf, Figma 1.38) needs one. */
class MainActivity : FlutterFragmentActivity() {
    private var pendingChallenge: MethodChannel.Result? = null
    private var pendingFolder: MethodChannel.Result? = null
    private var screen: MethodChannel? = null

    /** Reader with Volume Buttons Turn Page on (Figma 7.52): the keys go to it, not to the volume. */
    private var volumeKeys = false
    private var keys: MethodChannel? = null
    private val voice = VoiceNotes(this)

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED
        voice.onPermission(requestCode, granted)
        if (requestCode == NOTIFY_REQUEST) {
            // Nobody answers a question this fast: it wasn't shown.
            val shown = android.os.SystemClock.elapsedRealtime() - notifyAskedAt > 400
            pendingNotify?.success(if (granted || shown) granted else null)
            pendingNotify = null
        }
        if (requestCode == STORAGE_REQUEST) pendingSave?.invoke(granted).also { pendingSave = null }
    }

    /** "askNotifications" waiting for the answer. */
    private var pendingNotify: MethodChannel.Result? = null
    private var notifyAskedAt = 0L

    /** A save waiting on the storage permission (before Android 10). */
    private var pendingSave: ((Boolean) -> Unit)? = null

    /** Run [save] for a "saveImage"/"saveFile" call; before Android 10 public folders need the storage
     *  permission, asked for the first time it is needed. */
    private fun withStorage(result: MethodChannel.Result, save: () -> Boolean) {
        val perm = android.Manifest.permission.WRITE_EXTERNAL_STORAGE
        if (Build.VERSION.SDK_INT >= 29 || checkSelfPermission(perm) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
            result.success(save())
            return
        }
        pendingSave?.invoke(false)
        pendingSave = { granted -> result.success(granted && save()) }
        requestPermissions(arrayOf(perm), STORAGE_REQUEST)
    }

    /** Before Android 10: copy into a public folder and tell the media scanner. */
    @Suppress("DEPRECATION")
    private fun saveLegacy(src: java.io.File, folder: String, name: String): Boolean = runCatching {
        val dir = java.io.File(android.os.Environment.getExternalStoragePublicDirectory(folder), if (folder == android.os.Environment.DIRECTORY_PICTURES) "Booktale" else "")
        dir.mkdirs()
        val out = java.io.File(dir, name)
        src.copyTo(out, overwrite = true)
        android.media.MediaScannerConnection.scanFile(this, arrayOf(out.path), null, null)
        true
    }.getOrDefault(false)

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val dir = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_DOWN -> 1
            KeyEvent.KEYCODE_VOLUME_UP -> -1
            else -> 0
        }
        if (!volumeKeys || dir == 0) return super.dispatchKeyEvent(event)
        if (event.action == KeyEvent.ACTION_DOWN) keys?.invokeMethod("turn", dir)
        return true
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Splash (values-v31): fade Golpo out into the first Flutter frame instead of cutting.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { view ->
                view.animate().alpha(0f).setDuration(240).withEndAction { view.remove() }.start()
            }
        }
        // After the first page is up: waking WorkManager takes time the start can't spare.
        window.decorView.postDelayed({
            UpdateWorker.schedule(this)
            SyncWorker.schedule(this)
            SyncWorker.debugRun(this, intent)
            BackupWorker.schedule(this)
        }, 2000)
        // Edge to edge: Flutter draws under the clear status and navigation bars.
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) window.isNavigationBarContrastEnforced = false
        // Draw behind the camera cutout too, or the immersive reader (bars hidden) gets a black band there.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Bar icon colours come from Flutter (light or dark theme); setting them here would lock them.
            window.setDecorFitsSystemWindows(false)
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
        }
    }

    private var previewTts: android.speech.tts.TextToSpeech? = null
    private var previewPlayer: android.media.MediaPlayer? = null

    /** Voice page ▷: one line in [name]'s voice, on its own engine so read-aloud carries on untouched. */
    private fun preview(name: String) {
        previewTts?.shutdown()
        previewPlayer?.release()
        previewPlayer = null
        if (RustTts.isCloud(name) || LocalVoice.isLocal(name)) {
            Thread {
                val t0 = android.os.SystemClock.elapsedRealtime()
                val path = if (LocalVoice.isLocal(name)) {
                    val out = File(cacheDir, "local-preview.wav")
                    LocalVoice.synth(name, previewLine("en"), "en", 1f, out).ifEmpty { out.path }
                } else {
                    val key = RustTts.cloudKey(name) ?: "!no key saved".also { android.util.Log.i("Preview", "$name: $it") }.let { return@Thread }
                    RustTts.synth(name, key, previewLine(name.substringAfter(':').substringBefore('-')))
                }
                android.util.Log.i("Preview", "$name: ${android.os.SystemClock.elapsedRealtime() - t0} ms ${if (path.startsWith("!")) path else "ok"}")
                if (path.startsWith("!")) return@Thread
                runOnUiThread {
                    previewPlayer = android.media.MediaPlayer().apply {
                        setDataSource(path)
                        setOnPreparedListener { it.start() }
                        prepareAsync()
                    }
                }
            }.start()
            return
        }
        var engine: android.speech.tts.TextToSpeech? = null
        engine = android.speech.tts.TextToSpeech(this) { status ->
            val e = engine ?: return@TextToSpeech
            if (status != android.speech.tts.TextToSpeech.SUCCESS) return@TextToSpeech
            // No name: the device's own choice.
            val v = (if (name.isEmpty()) e.defaultVoice else e.voices.orEmpty().firstOrNull { it.name == name })
                ?: return@TextToSpeech
            e.voice = v
            e.speak(previewLine(v.locale.language), android.speech.tts.TextToSpeech.QUEUE_FLUSH, null, "preview")
        }
        previewTts = engine
    }

    override fun onDestroy() {
        previewTts?.shutdown()
        previewTts = null
        previewPlayer?.release()
        previewPlayer = null
        Translate.close()
        super.onDestroy()
    }

    private fun previewLine(language: String) = when (language) {
        "es" -> "Así suena esta voz al leer tus historias."
        "fr" -> "Voici comment cette voix lit vos histoires."
        "de" -> "So klingt diese Stimme, wenn sie deine Geschichten liest."
        "it" -> "Ecco come suona questa voce mentre legge le tue storie."
        "pt" -> "É assim que esta voz soa lendo as suas histórias."
        "id", "in" -> "Beginilah suara ini saat membacakan ceritamu."
        "ru" -> "Так этот голос будет читать ваши истории."
        "hi" -> "यह आवाज़ आपकी कहानियाँ ऐसे पढ़ेगी।"
        "bn" -> "এই কণ্ঠ আপনার গল্প এভাবেই পড়বে।"
        "ja" -> "この声であなたの物語を読み上げます。"
        "zh" -> "这个声音会这样为你朗读故事。"
        "ko" -> "이 목소리로 이야기를 읽어 드릴게요."
        "vi" -> "Đây là giọng sẽ đọc truyện của bạn."
        else -> "This is how this voice sounds reading your stories."
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/tts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val i = Intent(this, TtsService::class.java).setAction(TtsService.ACTION_START)
                        call.argument<Double>("speed")?.let { i.putExtra("speed", it.toFloat()) }
                        call.argument<Double>("pitch")?.let { i.putExtra("pitch", it.toFloat()) }
                        call.argument<String>("voice")?.let { i.putExtra("voice", it) }
                        call.argument<String>("book")?.let { i.putExtra("book", it) }
                        call.argument<Number>("id")?.let { i.putExtra("id", it.toLong()) }
                        call.argument<String>("lang")?.let { i.putExtra("lang", it) }
                        call.argument<String>("cover")?.let { i.putExtra("cover", it) }
                        startService(i)
                        result.success(null)
                    }
                    "state" -> result.success(TtsService.instance?.state())
                    "voices" -> TtsService.instance?.let { result.success(it.voices()) } ?: run {
                        // Not listening: ask the engine once, then let it go (Voice page 7.53).
                        var engine: android.speech.tts.TextToSpeech? = null
                        engine = android.speech.tts.TextToSpeech(this) { status ->
                            val e = engine!!
                            result.success(if (status == android.speech.tts.TextToSpeech.SUCCESS) TtsService.voiceList(e) else emptyList())
                            e.shutdown()
                        }
                    }
                    "speed", "pitch", "next", "previous", "pause", "play", "voice", "sleep", "restart" -> {
                        TtsService.instance?.control(call.method, call.arguments)
                        result.success(null)
                    }
                    "preview" -> {
                        preview(call.arguments as String)
                        result.success(null)
                    }
                    "localSpeed" -> Thread {
                        val speed = LocalVoice.measure(call.arguments as String)
                        runOnUiThread { result.success(speed) }
                    }.start()
                    "stats" -> result.success(TtsService.instance?.stats())
                    "stop" -> {
                        stopService(Intent(this, TtsService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/translate")
            .setMethodCallHandler { call, result -> Translate.handle(call.method, call.arguments as? Map<*, *>, result) }
        // Reader brightness (Figma 3.22): a window override, so leaving the reader (-1) restores the system level.
        keys = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/keys")
        screen = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/screen")
        screen!!.setMethodCallHandler { call, result ->
                when (call.method) {
                    // Notification tap (Figma 4.35 Open Recent): the tab to open, once.
                    "launchTab" -> {
                        if (intent.getStringExtra(EXTRA_TAB) in NEWS_TABS) cancelNews()
                        result.success(intent.getStringExtra(EXTRA_TAB))
                        intent.removeExtra(EXTRA_TAB)
                    }
                    // Update Settings (Figma 4.10) saved: reschedule the background check.
                    "scheduleUpdates" -> {
                        UpdateWorker.setSchedule(
                            this, call.argument<Int>("hours")!!, call.argument<Boolean>("wifi")!!,
                            call.argument<Boolean>("charging")!!,
                        )
                        result.success(null)
                    }
                    // Settings › Downloads › Save to (Figma 7.50): this app's folder on a removable SD card.
                    "sdCard" -> result.success(
                        getExternalFilesDirs(null).filterNotNull()
                            .firstOrNull { android.os.Environment.isExternalStorageRemovable(it) }?.path
                    )
                    // Settings › Notifications (Figma 7.51).
                    "notifyPrefs" -> result.success(Notify.get(this))
                    "setNotifyPrefs" -> {
                        Notify.set(
                            this, call.argument<Boolean>("backup")!!, call.argument<Int>("reminder")!!,
                            call.argument<Int>("quietFrom")!!, call.argument<Int>("quietTo")!!,
                        )
                        result.success(null)
                    }
                    // Figma 4.30 Notifications Off.
                    "notificationsOn" -> result.success(
                        androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled()
                    )
                    "notificationSettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        )
                        result.success(null)
                    }
                    // Figma 4.28: Android stops the background check. The user restricted the app's battery
                    // use, or Android put it in the restricted standby bucket; a battery exemption lifts both.
                    // ponytail: OEM task killers that leave neither trace go unseen.
                    "updatesPaused" -> {
                        val power = getSystemService(android.os.PowerManager::class.java)
                        val am = getSystemService(android.app.ActivityManager::class.java)
                        val usage = getSystemService(android.app.usage.UsageStatsManager::class.java)
                        val restricted = (Build.VERSION.SDK_INT >= 28 && am.isBackgroundRestricted) ||
                            (Build.VERSION.SDK_INT >= 30 && usage.appStandbyBucket >= android.app.usage.UsageStatsManager.STANDBY_BUCKET_RESTRICTED)
                        result.success((restricted && !power.isIgnoringBatteryOptimizations(packageName)) || autostartOff())
                    }
                    // Figma 0.21: battery limits still apply, so background checks may be paused.
                    "batteryLimited" -> {
                        val power = getSystemService(android.os.PowerManager::class.java)
                        result.success(!power.isIgnoringBatteryOptimizations(packageName) || autostartOff())
                    }
                    // Figma 4.29 Allow in Android Settings: the system "run in background" prompt.
                    "allowBackground" -> {
                        // Xiaomi: once the battery exemption is in place, Autostart is what still stops the check.
                        val power = getSystemService(android.os.PowerManager::class.java)
                        if (power.isIgnoringBatteryOptimizations(packageName) && autostartOff()) {
                            openAutostart()
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val ask = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                            .setData(android.net.Uri.parse("package:$packageName"))
                        try {
                            startActivity(ask)
                        } catch (_: android.content.ActivityNotFoundException) {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                        }
                        result.success(null)
                    }
                    // Android 13+: ask once there is something to notify about. Answers true or false, or null when
                    // Android no longer shows its question (refused before).
                    "askNotifications" -> {
                        val perm = android.Manifest.permission.POST_NOTIFICATIONS
                        if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(perm) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                            result.success(androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled())
                        } else {
                            pendingNotify?.success(null)
                            pendingNotify = result
                            notifyAskedAt = android.os.SystemClock.elapsedRealtime()
                            requestPermissions(arrayOf(perm), NOTIFY_REQUEST)
                        }
                    }
                    "brightness" -> {
                        val own = window.attributes.screenBrightness
                        result.success(
                            if (own >= 0) own.toDouble()
                            else Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0
                        )
                    }
                    "setBrightness" -> {
                        window.attributes = window.attributes.apply {
                            screenBrightness = (call.arguments as Double).toFloat()
                        }
                        result.success(null)
                    }
                    // AI provider keys, sealed by the Android Keystore (Secrets.kt).
                    "seal" -> result.success(Secrets.seal(call.arguments as String))
                    "unseal" -> result.success(Secrets.open(call.arguments as String))
                    // Reader rail (Figma 3.67): keep the system back swipe off it while it shows.
                    // Rects in dp as [left, top, right, bottom]; Android honours at most 200 dp per edge.
                    // Share a quote (Figma Mode Bar > Share) through the system share sheet.
                    "share" -> {
                        val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                            .putExtra(Intent.EXTRA_TEXT, call.arguments as String)
                        startActivity(Intent.createChooser(send, null))
                        result.success(null)
                    }
                    // In-app update (Figma 7.72c): the downloaded APK to Android's installer. False, with Android's
                    // "Install unknown apps" page opened, until Booktale is allowed to install.
                    "installApk" -> {
                        if (android.os.Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            startActivity(Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                android.net.Uri.parse("package:$packageName")))
                            result.success(false)
                        } else {
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this, "$packageName.files", java.io.File(call.arguments as String))
                            startActivity(Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(true)
                        }
                    }
                    // Image viewer (Figma 3.59): Share and Save an illustration.
                    "shareImage" -> {
                        val src = java.io.File(call.arguments as String)
                        val dir = java.io.File(cacheDir, "shared").apply { mkdirs() }
                        val copy = java.io.File(dir, src.name).also { src.copyTo(it, overwrite = true) }
                        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.files", copy)
                        val send = Intent(Intent.ACTION_SEND).setType("image/*")
                            .putExtra(Intent.EXTRA_STREAM, uri)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        startActivity(Intent.createChooser(send, null))
                        result.success(null)
                    }
                    "saveImage" -> withStorage(result) { saveImage(java.io.File(call.arguments as String)) }
                    // Export as EPUB (Figma 2.49): a copy in Downloads, and Share.
                    "saveFile" -> withStorage(result) { saveDownload(java.io.File(call.arguments as String)) }
                    "shareFile" -> {
                        val src = java.io.File(call.arguments as String)
                        val dir = java.io.File(cacheDir, "shared").apply { mkdirs() }
                        val copy = java.io.File(dir, src.name).also { src.copyTo(it, overwrite = true) }
                        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.files", copy)
                        val send = Intent(Intent.ACTION_SEND).setType("application/epub+zip")
                            .putExtra(Intent.EXTRA_STREAM, uri)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        startActivity(Intent.createChooser(send, null))
                        result.success(null)
                    }
                    // Downloads (Figma 7.16): free space for the footer; wake the download worker.
                    "freeSpace" -> result.success(android.os.StatFs(filesDir.path).availableBytes)
                    "startDownloads" -> {
                        val wifi = call.arguments as Boolean
                        getSharedPreferences("downloads", MODE_PRIVATE).edit().putBoolean("wifi", wifi).apply()
                        DownloadWorker.start(this, wifi)
                        result.success(null)
                    }
                    "volumeKeys" -> {
                        volumeKeys = call.arguments as Boolean
                        result.success(null)
                    }
                    "keepOn" -> {
                        val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.arguments as Boolean) window.addFlags(flag) else window.clearFlags(flag)
                        result.success(null)
                    }
                    // How long a toast should stay for this person (Accessibility > Time to take action).
                    "readingTime" -> {
                        val ms = call.argument<Int>("ms")!!
                        val am = getSystemService(android.view.accessibility.AccessibilityManager::class.java)
                        val flags = android.view.accessibility.AccessibilityManager.FLAG_CONTENT_TEXT or
                            if (call.argument<Boolean>("button") == true) android.view.accessibility.AccessibilityManager.FLAG_CONTENT_CONTROLS else 0
                        result.success(if (Build.VERSION.SDK_INT >= 29) am.getRecommendedTimeoutMillis(ms, flags) else ms)
                    }
                    // Source Menu > Open in Browser (Figma 2.11).
                    "openUrl" -> {
                        startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(call.arguments as String)))
                        result.success(null)
                    }
                    // Hidden Shelf (Figma 1.38, 1.42): fingerprint, face or the screen lock.
                    "canUnlock" -> result.success(
                        getSystemService(android.app.KeyguardManager::class.java).isDeviceSecure
                    )
                    "unlock" -> unlock(call.arguments as String, result)
                    "setAppIcon" -> {
                        // Enable the chosen launcher alias first, then turn the rest off.
                        val pick = call.arguments as String
                        val names = listOf("Paper", "Ember", "Halftone", "HalftoneDark", "Night", "Ink")
                        for (n in names.sortedBy { it != pick }) packageManager.setComponentEnabledSetting(
                            android.content.ComponentName(packageName, "app.booktale.Icon$n"),
                            if (n == pick) android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                            else android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                            android.content.pm.PackageManager.DONT_KILL_APP,
                        )
                        result.success(true)
                    }
                    "excludeGestures" -> {
                        val d = resources.displayMetrics.density
                        @Suppress("UNCHECKED_CAST")
                        val rects = (call.arguments as List<List<Double>>).map {
                            Rect((it[0] * d).toInt(), (it[1] * d).toInt(), (it[2] * d).toInt(), (it[3] * d).toInt())
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) window.decorView.systemGestureExclusionRects = rects
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/voice")
            .setMethodCallHandler { call, result -> voice.handle(call.method, call.arguments, result) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/webfetch")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "get" -> WebFetcher.get(this, call.argument<String>("url")!!) { result.success(it) }
                    "request" -> WebFetcher.request(
                        this,
                        call.argument<String>("url")!!,
                        call.argument<String>("method") ?: "GET",
                        call.argument<Map<String, String>>("form"),
                        call.argument<String>("cookie"),
                    ) { result.success(it) }
                    "destroy" -> {
                        WebFetcher.destroy()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/drive")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "token" -> Drive.token(this, call.argument<Boolean>("interactive") ?: false, result)
                    "clear" -> Drive.clear(this, call.argument<String>("token")!!, result)
                    "forget" -> Drive.forget(this, call.argument<String>("email")!!, result)
                    "dropbox" -> DropboxAuth.signIn(this, call.argument<Boolean>("change") ?: false, result)
                    "dropboxReady" -> result.success(DropboxAuth.key(this).isNotEmpty())
                    "tracker" -> TrackerAuth.signIn(this, call, result)
                    "trackerClient" -> result.success(TrackerAuth.clientId(this, call.argument<String>("service")!!))
                    "trackerSecret" -> result.success(TrackerAuth.clientId(this, call.argument<String>("service")!! + "_secret"))
                    "findCalibre" -> FindCalibre.start(this, result)
                    "driveApps" -> result.success(DriveFiles.installed(this))
                    "drivePick" -> DriveFiles.pick(this, call.arguments as String, result)
                    "device" -> result.success(SyncWorker.device(this))
                    "schedule" -> {
                        SyncWorker.setSchedule(this, call.argument<Int>("minutes") ?: 0, call.argument<Boolean>("wifi") ?: false)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/folder")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "where" -> result.success(Folder.where())
                    "root" -> result.success(Folder.root())
                    "lost" -> result.success(Folder.lost())
                    "pick" -> {
                        pendingFolder?.success(null)
                        pendingFolder = result
                        startActivityForResult(Folder.pickIntent(), Folder.REQUEST)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/challenge")
            .setMethodCallHandler { call, result ->
                if (call.method == "forget") {
                    sendBroadcast(Intent(this, ForgetSites::class.java).putExtra("urls", call.argument<List<String>>("urls")!!.toTypedArray()))
                    return@setMethodCallHandler result.success(null)
                }
                if (call.method !in setOf("solve", "signIn", "render")) return@setMethodCallHandler result.notImplemented()
                pendingChallenge?.success(null) // a newer request replaces an unanswered one
                pendingChallenge = result
                startActivityForResult(
                    Intent(this, ChallengeActivity::class.java)
                        .putExtra(ChallengeActivity.EXTRA_URL, call.argument<String>("url"))
                        .putExtra(ChallengeActivity.EXTRA_NAME, call.argument<String>("name"))
                        .putExtra(ChallengeActivity.EXTRA_HOME, call.argument<String>("home"))
                        .putExtra(ChallengeActivity.EXTRA_FRESH, call.argument<Boolean>("fresh") ?: false)
                        .putExtra(ChallengeActivity.EXTRA_HIDDEN, call.method == "render" || call.argument<Boolean>("hidden") == true)
                        .putExtra(ChallengeActivity.EXTRA_WAIT, call.argument<String>("wait"))
                        .putExtra(
                            ChallengeActivity.EXTRA_COLORS,
                            call.argument<List<Number>>("colors")?.map { it.toInt() }?.toIntArray(),
                        )
                        .putExtra(ChallengeActivity.EXTRA_SIGN_IN, call.method == "signIn"),
                    REQUEST_CHALLENGE,
                )
            }
    }

    /** System unlock sheet; true when the person got through. No screen lock set: true (nothing to check). */
    private fun unlock(title: String, result: MethodChannel.Result) {
        val keyguard = getSystemService(android.app.KeyguardManager::class.java)
        if (!keyguard.isDeviceSecure) return result.success(true)
        // androidx.biometric: fingerprint on Android 7–8 too, and the screen lock on every version.
        val auth = androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK or
            androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
        val info = androidx.biometric.BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle(UNLOCK_HINT)
            .setAllowedAuthenticators(auth)
            .build()
        var answered = false
        fun answer(ok: Boolean) {
            if (!answered) result.success(ok)
            answered = true
        }
        androidx.biometric.BiometricPrompt(
            this,
            androidx.core.content.ContextCompat.getMainExecutor(this),
            object : androidx.biometric.BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: androidx.biometric.BiometricPrompt.AuthenticationResult) = answer(true)
                override fun onAuthenticationError(code: Int, msg: CharSequence) = answer(false)
            },
        ).authenticate(info)
    }

    /** Copy an illustration into Pictures/Booktale. False before Android 10 (that needs a storage permission). */
    private fun saveImage(src: java.io.File): Boolean {
        if (Build.VERSION.SDK_INT < 29) return saveLegacy(src, android.os.Environment.DIRECTORY_PICTURES, "booktale-${src.name}")
        val mime = when (src.extension.lowercase()) {
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            else -> "image/jpeg"
        }
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, "booktale-${src.name}")
            put(android.provider.MediaStore.Images.Media.MIME_TYPE, mime)
            put(android.provider.MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Booktale")
        }
        val uri = contentResolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
        contentResolver.openOutputStream(uri)?.use { out -> src.inputStream().use { it.copyTo(out) } } ?: return false
        return true
    }

    /** Copy an exported file (EPUB, notes, backup) into Downloads. */
    private fun saveDownload(src: java.io.File): Boolean {
        if (Build.VERSION.SDK_INT < 29) return saveLegacy(src, android.os.Environment.DIRECTORY_DOWNLOADS, src.name)
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.Downloads.DISPLAY_NAME, src.name)
            put(android.provider.MediaStore.Downloads.MIME_TYPE, "application/epub+zip")
        }
        val uri = contentResolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: return false
        contentResolver.openOutputStream(uri)?.use { out -> src.inputStream().use { it.copyTo(out) } } ?: return false
        return true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        SyncWorker.debugRun(this, intent)
        if (DropboxAuth.onIntent(this, intent)) return
        if (TrackerAuth.onIntent(intent)) return
        intent.getStringExtra(EXTRA_TAB)?.let {
            if (it in NEWS_TABS) cancelNews()
            screen?.invokeMethod("openTab", it)
        }
    }

    /** The Open Recent action doesn't auto-cancel like a tap on the notification does. */
    private val xiaomi = Build.MANUFACTURER.lowercase() in setOf("xiaomi", "redmi", "poco")

    /// Xiaomi (MIUI, HyperOS) keeps a closed app from starting, WorkManager's checks included, until the user turns
    /// on Autostart; Android itself shows no trace of it. The switch is app op 10008, read through the hidden
    /// checkOpNoThrow(int, int, String). False off Xiaomi, or if the op can't be read.
    private fun autostartOff(): Boolean {
        if (!xiaomi) return false
        return runCatching {
            val ops = getSystemService(android.app.AppOpsManager::class.java)
            val check = android.app.AppOpsManager::class.java.getMethod(
                "checkOpNoThrow", Int::class.javaPrimitiveType, Int::class.javaPrimitiveType, String::class.java,
            )
            check.invoke(ops, 10008, applicationInfo.uid, packageName) as Int != android.app.AppOpsManager.MODE_ALLOWED
        }.getOrDefault(false)
    }

    /// Xiaomi's Autostart list, else this app's settings page (Autostart is a row there on HyperOS).
    private fun openAutostart() {
        val list = Intent().setClassName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity")
        try {
            startActivity(list)
            // The list opens at the top, not at this app: say what to switch on (a system toast shows over Settings).
            android.widget.Toast.makeText(this, "Turn on Booktale here so it can check for new chapters", android.widget.Toast.LENGTH_LONG).show()
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:$packageName")))
        }
    }

    private fun cancelNews() = androidx.core.app.NotificationManagerCompat.from(this).run {
        cancel(UpdateWorker.ID)
        cancel(UpdateWorker.PROBLEMS_ID)
    }

    /** Leaving the app: the widgets catch up, a moment later so the reader's last page and minutes are saved first. */
    override fun onStop() {
        super.onStop()
        val app = applicationContext
        android.os.Handler(mainLooper).postDelayed({ Thread { Widgets.refresh(app) }.start() }, 700)
    }

    override fun onResume() {
        super.onResume()
        DropboxAuth.onResume()
        TrackerAuth.onResume()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == Drive.REQUEST) return Drive.onResult(this, data)
        if (requestCode == DriveFiles.REQUEST) return DriveFiles.onResult(this, resultCode, data)
        if (requestCode == Folder.REQUEST) {
            // {"where": "Documents/Booktale", "again"?}, {"error": "..."}, or null when nothing was picked.
            val r = Folder.picked(resultCode, data)
            pendingFolder?.success(r?.fold({ it }, { mapOf("error" to it.message) }))
            pendingFolder = null
            return
        }
        if (requestCode != REQUEST_CHALLENGE) return
        val solved = resultCode == RESULT_OK && data != null
        pendingChallenge?.success(
            if (!solved) null else mapOf(
                "cookie" to data!!.getStringExtra("cookie"),
                "userAgent" to data.getStringExtra("userAgent"),
                "ms" to data.getLongExtra("ms", 0),
                "html" to data.getStringExtra("htmlFile")?.let { File(it).run { readText().also { delete() } } },
            )
        )
        pendingChallenge = null
    }

    companion object {
        private const val REQUEST_CHALLENGE = 7
        private const val STORAGE_REQUEST = 11
        private const val NOTIFY_REQUEST = 8
        const val EXTRA_TAB = "tab"

        /** Targets that show what the update notifications say, so opening one clears them. */
        private val NEWS_TABS = setOf("recent", "problems")
        private const val UNLOCK_HINT = "Use your fingerprint, face or screen lock."
    }
}
