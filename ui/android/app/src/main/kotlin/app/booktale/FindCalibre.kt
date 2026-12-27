package app.booktale

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

/** Add Books From: a Calibre content server on this Wi-Fi, which announces itself as `_calibre._tcp`. Looks for a few
 *  seconds and answers `{name, address}` of the first one, or null. */
object FindCalibre {
    fun start(context: Context, result: MethodChannel.Result) {
        val nsd = context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return result.success(null)
        val main = Handler(Looper.getMainLooper())
        var done = false
        var resolving = false
        lateinit var finder: NsdManager.DiscoveryListener
        fun finish(found: Map<String, String>?) {
            main.post {
                if (done) return@post
                done = true
                main.removeCallbacksAndMessages(null)
                runCatching { nsd.stopServiceDiscovery(finder) }
                result.success(found)
            }
        }
        finder = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(info: NsdServiceInfo) {
                if (resolving || done) return
                resolving = true
                @Suppress("DEPRECATION") // its replacement needs Android 14
                nsd.resolveService(info, object : NsdManager.ResolveListener {
                    override fun onServiceResolved(s: NsdServiceInfo) {
                        @Suppress("DEPRECATION")
                        val host = s.host ?: return finish(null)
                        val at = host.hostAddress?.substringBefore('%') ?: return finish(null)
                        val address = if (host is Inet4Address) at else "[$at]"
                        finish(mapOf("name" to s.serviceName, "address" to "$address:${s.port}"))
                    }

                    override fun onResolveFailed(s: NsdServiceInfo, code: Int) {
                        resolving = false
                    }
                })
            }

            override fun onStartDiscoveryFailed(type: String, code: Int) = finish(null)
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onServiceLost(info: NsdServiceInfo) {}
        }
        runCatching { nsd.discoverServices("_calibre._tcp", NsdManager.PROTOCOL_DNS_SD, finder) }
            .onFailure { return result.success(null) }
        main.postDelayed({ finish(null) }, 6000)
    }
}
