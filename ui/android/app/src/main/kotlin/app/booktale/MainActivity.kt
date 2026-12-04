package app.booktale

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "booktale/tts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        startService(Intent(this, TtsService::class.java).setAction(TtsService.ACTION_START))
                        result.success(null)
                    }
                    "speed", "next", "pause", "play" -> {
                        TtsService.instance?.control(call.method, call.arguments)
                        result.success(null)
                    }
                    "stats" -> result.success(TtsService.instance?.stats())
                    "stop" -> {
                        stopService(Intent(this, TtsService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
