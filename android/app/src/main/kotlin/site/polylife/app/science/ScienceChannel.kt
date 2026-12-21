package site.polylife.app.science

import android.content.*
import android.os.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class ScienceChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "polylife/science")
    private val main = Handler(Looper.getMainLooper())
    private var current: Task? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "execute" -> {
                    val code = call.arguments as? ByteArray
                    if (current != null || code == null || code.size > 65536) {
                        result.error("unavailable", null, null)
                    } else {
                        val task = Task(code, result)
                        current = task
                        task.start()
                    }
                }
                "cancel" -> {
                    current?.finish("cancelled")
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        current?.finish("cancelled")
        channel.setMethodCallHandler(null)
    }

    private inner class Task(val code: ByteArray, val result: MethodChannel.Result) : ServiceConnection {
        private val timeout = Runnable { finish("timeout") }
        private var bound = false
        fun start() {
            main.postDelayed(timeout, 15000)
            bound = runCatching {
                context.bindService(Intent(context, ScienceService::class.java), this, Context.BIND_AUTO_CREATE)
            }.getOrDefault(false)
            if (!bound) finish("unavailable")
        }
        fun finish(error: String?, bytes: ByteArray? = null) {
            if (current !== this) return
            current = null
            main.removeCallbacks(timeout)
            if (bound) context.unbindService(this)
            if (error != null) result.error(error, null, null) else result.success(bytes)
        }
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (current !== this) return
            val message = Message.obtain(null, 0)
            message.data.putByteArray("code", code)
            message.replyTo = Messenger(Handler(Looper.getMainLooper()) { response ->
                val output = response.data.getByteArray("output")
                when {
                    response.what == 2 -> finish("timeout")
                    output == null || output.size > 16384 -> finish("execution_failed")
                    else -> finish(null, output)
                }
                true
            })
            try { Messenger(binder).send(message) } catch (_: RemoteException) { finish("unavailable") }
        }
        override fun onServiceDisconnected(name: ComponentName) = finish("execution_failed")
        override fun onBindingDied(name: ComponentName) = finish("unavailable")
        override fun onNullBinding(name: ComponentName) = finish("unavailable")
    }
}
