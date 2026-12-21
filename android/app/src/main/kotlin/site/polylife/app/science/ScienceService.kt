package site.polylife.app.science

import android.app.Service
import android.content.Intent
import android.os.*
import androidx.annotation.Keep
import kotlin.concurrent.thread

@Keep
class ScienceService : Service() {
    private external fun evaluate(script: ByteArray): ByteArray?

    private val main = Handler(Looper.getMainLooper())
    private var busy = false

    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { request ->
        val reply = request.replyTo ?: return@Handler true
        val code = request.data.getByteArray("code") ?: return@Handler true
        if (busy || code.size > 65536) {
            reply.send(Message.obtain(null, 1))
            return@Handler true
        }
        busy = true
        val watchdog = Runnable { Process.killProcess(Process.myPid()) }
        main.postDelayed(watchdog, 12000)
        thread(name = "QuickJS") {
            val start = SystemClock.elapsedRealtime()
            val result = runCatching {
                System.loadLibrary("polylife_science")
                evaluate(code)
            }.getOrNull()
            val elapsed = SystemClock.elapsedRealtime() - start
            main.post {
                main.removeCallbacks(watchdog)
                busy = false
                val response = Message.obtain(null, if (result != null) 0 else if (elapsed >= 5000) 2 else 1)
                response.data.putByteArray("output", result)
                runCatching { reply.send(response) }
            }
        }
        true
    })

    override fun onBind(intent: Intent): IBinder = endpoint.binder
}
